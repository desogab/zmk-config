<#
corne-display-follow (Windows): when this PC receives the "pull display" hotkey
(F18, sent by the Corne's host_* macro right after selecting this PC's BT
profile), switch each monitor to the input this PC is plugged into, over DDC/CI.

It also follows keyboards that keep only one Bluetooth host connected at a time
(e.g. the Akko 5075B Plus): switching such a keyboard to this PC's profile makes
it reconnect here, and its BLE HID device appearing pulls the monitors.

Native only: RegisterHotKey (user32), Win32_DeviceChangeEvent (WMI), DDC/CI via dxva2.dll, monitor model from
the EDID via WMI (WmiMonitorID). No extra apps.

Usage:
  .\corne-display-follow.ps1 -Map "P2719H=15,S2421HGF=17"   # listen for F18 and -Devices
  .\corne-display-follow.ps1 -Probe                          # list monitors, models, inputs
  .\corne-display-follow.ps1 -Map "P2719H=15" -SetOnce       # switch once and exit (test)

-Map: comma-separated MODEL=INPUT rules. MODEL is matched case-insensitively
against the EDID name (e.g. "DELL P2719H"). A rule "*=17" matches every monitor.
Monitors that match no rule are left alone.

-Devices: comma-separated VID:PID (hex) of Bluetooth LE keyboards that pull the
monitors when they connect to this PC. Default: Akko 5075B Plus (25A7:2420).
-Devices "" listens for F18 only.

VCP 0x60 input values (MCCS): DP = 15 (0x0F), HDMI1 = 17 (0x11), HDMI2 = 18 (0x12).
Dell reports the current input as 0xNNVV; the low byte is the active input.
#>
param(
    [string]$Map = "P2719H=15,S2421HGF=17",
    [string]$Devices = "25A7:2420",
    [switch]$Probe,
    [switch]$SetOnce,
    [string]$LogPath = "$env:LOCALAPPDATA\corne-display-follow\corne-display-follow.log"
)

$ErrorActionPreference = 'Stop'

Add-Type -ReferencedAssemblies System.Management -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;

public static class CorneFollow
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR
    {
        public IntPtr hPhysicalMonitor;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szPhysicalMonitorDescription;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct MONITORINFOEX
    {
        public int cbSize;
        public int rcLeft, rcTop, rcRight, rcBottom;
        public int wkLeft, wkTop, wkRight, wkBottom;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string szDevice;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public uint StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct MSG
    {
        public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam;
        public uint time; public int ptX; public int ptY;
    }

    delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr lprcMonitor, IntPtr data);

    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc cb, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string device, uint index, ref DISPLAY_DEVICE dd, uint flags);
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG msg, IntPtr hWnd, uint min, uint max);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint count, [Out] PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint count, PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll")] static extern bool SetVCPFeature(IntPtr hMonitor, byte code, uint value);
    [DllImport("dxva2.dll")] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr hMonitor, byte code, IntPtr type, out uint current, out uint maximum);

    const byte VCP_INPUT = 0x60;
    const uint VK_F18 = 0x81;
    const uint MOD_NOREPEAT = 0x4000;
    const uint WM_HOTKEY = 0x0312;
    const uint EDD_GET_DEVICE_INTERFACE_NAME = 1;

    public static string LogFile;
    static List<string> ruleModels = new List<string>();
    static List<uint> ruleInputs = new List<uint>();

    public class Monitor
    {
        public PHYSICAL_MONITOR[] Handles;
        public string Model;   // EDID name, e.g. "DELL P2719H", or the PnP id if WMI has no name
    }

    public static void Log(string message)
    {
        string line = DateTime.Now.ToString("s") + " " + message;
        Console.WriteLine(line);
        if (!string.IsNullOrEmpty(LogFile))
        {
            try { File.AppendAllText(LogFile, line + Environment.NewLine); } catch { }
        }
    }

    public static void AddRule(string model, uint input)
    {
        ruleModels.Add(model);
        ruleInputs.Add(input);
    }

    // PnP id (e.g. "DELA0F8") -> EDID friendly name, from root\wmi WmiMonitorID.
    static Dictionary<string, string> EdidNames()
    {
        var names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using (var searcher = new ManagementObjectSearcher(@"root\wmi", "SELECT InstanceName, UserFriendlyName FROM WmiMonitorID"))
            {
                foreach (ManagementObject mo in searcher.Get())
                {
                    string instance = (string)mo["InstanceName"];   // DISPLAY\DELA0F8\5&..._0
                    ushort[] raw = mo["UserFriendlyName"] as ushort[];
                    if (instance == null || raw == null) continue;
                    var chars = new List<char>();
                    foreach (ushort c in raw) { if (c == 0) break; chars.Add((char)c); }
                    string[] parts = instance.Split('\\');
                    if (parts.Length > 1) names[parts[1]] = new string(chars.ToArray()).Trim();
                }
            }
        }
        catch (Exception e) { Log("WMI monitor names unavailable: " + e.Message); }
        return names;
    }

    static string PnpId(IntPtr hMonitor)
    {
        var info = new MONITORINFOEX();
        info.cbSize = Marshal.SizeOf(typeof(MONITORINFOEX));
        if (!GetMonitorInfo(hMonitor, ref info)) return null;
        var dd = new DISPLAY_DEVICE();
        dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        if (!EnumDisplayDevices(info.szDevice, 0, ref dd, EDD_GET_DEVICE_INTERFACE_NAME)) return null;
        // \\?\DISPLAY#DELA0F8#5&...#{e6f07b5f-...}
        string[] parts = (dd.DeviceID ?? "").Split('#');
        return parts.Length > 1 ? parts[1] : null;
    }

    static List<Monitor> OpenMonitors()
    {
        var names = EdidNames();
        var result = new List<Monitor>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate (IntPtr h, IntPtr dc, IntPtr r, IntPtr d)
        {
            uint n;
            if (GetNumberOfPhysicalMonitorsFromHMONITOR(h, out n) && n > 0)
            {
                var arr = new PHYSICAL_MONITOR[n];
                if (GetPhysicalMonitorsFromHMONITOR(h, n, arr))
                {
                    string pnp = PnpId(h);
                    string model = pnp == null ? "unknown" : (names.ContainsKey(pnp) ? names[pnp] : pnp);
                    result.Add(new Monitor { Handles = arr, Model = model });
                }
            }
            return true;
        }, IntPtr.Zero);
        return result;
    }

    static void CloseMonitors(List<Monitor> all)
    {
        foreach (var m in all) DestroyPhysicalMonitors((uint)m.Handles.Length, m.Handles);
    }

    static int TargetFor(string model)
    {
        for (int i = 0; i < ruleModels.Count; i++)
        {
            string match = ruleModels[i];
            if (match == "*" || model.IndexOf(match, StringComparison.OrdinalIgnoreCase) >= 0) return (int)ruleInputs[i];
        }
        return -1;
    }

    static int ReadInput(Monitor m)
    {
        foreach (var p in m.Handles)
        {
            uint cur, max;
            if (GetVCPFeatureAndVCPFeatureReply(p.hPhysicalMonitor, VCP_INPUT, IntPtr.Zero, out cur, out max)) return (int)(cur & 0xFF);
        }
        return -1;
    }

    public static void Probe()
    {
        var all = OpenMonitors();
        try
        {
            foreach (var m in all)
            {
                int input = ReadInput(m);
                int target = TargetFor(m.Model);
                Log(string.Format("monitor '{0}': input {1}; rule {2}", m.Model,
                    input < 0 ? "no DDC reply" : string.Format("0x{0:X2} = {0}", input),
                    target < 0 ? "none" : target.ToString()));
            }
            if (all.Count == 0) Log("no physical monitors found");
        }
        finally { CloseMonitors(all); }
    }

    // Switch one monitor (by model) to `input`, confirming and retrying because
    // DDC can briefly fail while the video link retrains after a switch.
    static void Pull(string model, uint input, string reason)
    {
        string label = reason + " [" + model + "]";
        for (int attempt = 1; attempt <= 5; attempt++)
        {
            var all = OpenMonitors();
            try
            {
                Monitor m = all.Find(x => x.Model == model);
                if (m == null) { Log(label + ": monitor gone"); return; }
                if (attempt == 1 && ReadInput(m) == (int)input) { Log(label + ": already on input " + input); return; }
                foreach (var p in m.Handles) SetVCPFeature(p.hPhysicalMonitor, VCP_INPUT, input);
            }
            finally { CloseMonitors(all); }

            Thread.Sleep(1500);

            var check = OpenMonitors();
            try
            {
                Monitor m = check.Find(x => x.Model == model);
                int now = m == null ? -1 : ReadInput(m);
                if (now == (int)input) { Log(string.Format("{0}: switched to input {1} (attempt {2})", label, input, attempt)); return; }
                Log(string.Format("{0}: attempt {1} not confirmed{2}", label, attempt, now < 0 ? " (no DDC reply)" : ""));
            }
            finally { CloseMonitors(check); }
        }
        Log(label + ": giving up after 5 attempts");
    }

    static int busy = 0;

    public static void PullAll(string reason)
    {
        // F18 and device connects can arrive together; one pass is enough.
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        try { PullAllNow(reason); }
        finally { Interlocked.Exchange(ref busy, 0); }
    }

    static void PullAllNow(string reason)
    {
        var models = new List<string>();
        var all = OpenMonitors();
        try { foreach (var m in all) models.Add(m.Model); }
        finally { CloseMonitors(all); }
        if (models.Count == 0) { Log(reason + ": no DDC monitors found"); return; }

        var threads = new List<Thread>();
        foreach (string model in models)
        {
            int target = TargetFor(model);
            if (target < 0) { Log(reason + " [" + model + "]: no rule, left alone"); continue; }
            string mdl = model;
            var t = new Thread(() => Pull(mdl, (uint)target, reason));
            t.Start();
            threads.Add(t);
        }
        foreach (var t in threads) t.Join();
    }

    // BLE HID devnodes look like HID\{00001812-...}_DEV_VID&0225A7_PID&2420_REV&...&COL01\...
    // They exist only while the keyboard is connected to this PC.
    static List<Regex> devicePatterns = new List<Regex>();
    static List<string> deviceIds = new List<string>();
    static bool[] devicePresent;
    static readonly object deviceLock = new object();

    public static void AddDevice(string vid, string pid)
    {
        deviceIds.Add(vid.ToUpper() + ":" + pid.ToUpper());
        devicePatterns.Add(new Regex(@"^HID\\\{00001812-[^}]*\}_DEV_VID&0[12]" + vid + "_PID&" + pid + "_", RegexOptions.IgnoreCase));
    }

    // Which watched devices have a BLE HID devnode present right now.
    static bool[] PresentDevices()
    {
        var present = new bool[devicePatterns.Count];
        using (var searcher = new ManagementObjectSearcher("SELECT DeviceID FROM Win32_PnPEntity WHERE DeviceID LIKE '%00001812%'"))
        {
            foreach (ManagementObject mo in searcher.Get())
            {
                string id = (string)mo["DeviceID"];
                if (id == null) continue;
                for (int i = 0; i < devicePatterns.Count; i++)
                    if (devicePatterns[i].IsMatch(id)) present[i] = true;
            }
        }
        return present;
    }

    static void CheckDevices()
    {
        bool[] now;
        try { now = PresentDevices(); }
        catch (Exception e) { Log("device query failed: " + e.Message); return; }
        var connected = new List<string>();
        lock (deviceLock)
        {
            for (int i = 0; i < now.Length; i++)
                if (now[i] && !devicePresent[i]) connected.Add(deviceIds[i]);
            devicePresent = now;
        }
        foreach (string id in connected) PullAll(id + " connected");
    }

    // Win32_DeviceChangeEvent is pushed by Windows (no polling); it says only
    // that something changed, so compare the present set with the last one.
    // Removals (EventType 3) must be seen too, or a disconnect is missed and the
    // next connect looks like no change.
    static void WatchDevices()
    {
        if (devicePatterns.Count == 0) return;
        devicePresent = PresentDevices();   // already connected at startup: no pull
        var watcher = new ManagementEventWatcher(new WqlEventQuery("SELECT * FROM Win32_DeviceChangeEvent WHERE EventType = 2 OR EventType = 3"));
        watcher.EventArrived += delegate { CheckDevices(); };
        watcher.Start();
        var state = new List<string>();
        for (int i = 0; i < deviceIds.Count; i++) state.Add(deviceIds[i] + (devicePresent[i] ? " (connected now)" : ""));
        Log("watching " + string.Join(", ", state.ToArray()));
    }

    public static void Listen()
    {
        if (!RegisterHotKey(IntPtr.Zero, 1, MOD_NOREPEAT, VK_F18))
        {
            Log("RegisterHotKey(F18) failed: error " + Marshal.GetLastWin32Error() + " (another program owns F18?)");
            return;
        }
        var rules = new List<string>();
        for (int i = 0; i < ruleModels.Count; i++) rules.Add(ruleModels[i] + "=" + ruleInputs[i]);
        Log("listening for F18; rules: " + string.Join(" ", rules.ToArray()));
        WatchDevices();
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
        {
            if (msg.message == WM_HOTKEY) PullAll("F18 received");
        }
    }
}
'@

$logDir = Split-Path -Parent $LogPath
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
[CorneFollow]::LogFile = $LogPath

foreach ($rule in ($Map -split ',')) {
    $parts = $rule.Trim() -split '=', 2
    if ($parts.Count -ne 2 -or $parts[1] -notmatch '^\d+$') { throw "bad rule '$rule'; use MODEL=INPUT" }
    [CorneFollow]::AddRule($parts[0].Trim(), [uint32]$parts[1])
}

foreach ($device in ($Devices -split ',' | Where-Object { $_.Trim() })) {
    if ($device.Trim() -notmatch '^([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4})$') { throw "bad device '$device'; use VID:PID in hex" }
    [CorneFollow]::AddDevice($Matches[1], $Matches[2])
}

if ($Probe) { [CorneFollow]::Probe(); return }
if ($SetOnce) { [CorneFollow]::PullAll("manual"); return }
[CorneFollow]::Listen()
